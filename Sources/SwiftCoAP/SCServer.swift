//
//  SCServer.swift
//  SwiftCoAP
//
//  Created by Wojtek Kordylewski on 03.06.15.
//  Copyright (c) 2015 Wojtek Kordylewski. All rights reserved.
//

import Foundation

// MARK: - SCServerDelegate

public protocol SCServerDelegate: AnyObject {
    /// An error occurred during or before transmission (see `SCServerErrorCode`).
    func swiftCoapServer(_ server: SCServer, didFailWithError error: NSError)

    /// A request on a particular resource was handled with the given response code.
    func swiftCoapServer(
        _ server: SCServer,
        didHandleRequestWithCode requestCode: SCCodeValue,
        forResource resource: SCResourceModel,
        withResponseCode responseCode: SCCodeValue
    )

    /// A request was rejected with the supplied error code.
    func swiftCoapServer(
        _ server: SCServer,
        didRejectRequestWithCode requestCode: SCCodeValue,
        forPath path: String,
        withResponseCode responseCode: SCCodeValue
    )

    /// A separate response was processed.
    func swiftCoapServer(_ server: SCServer, didSendSeparateResponseMessage: SCMessage, number: Int)

    /// Notifying registered observers of a resource change.
    func swiftCoapServer(_ server: SCServer, willUpdatedObserversForResource resource: SCResourceModel)
}

// MARK: - SCServerErrorCode

public enum SCServerErrorCode: Int, Sendable {
    case transportLayerError
    case receivedInvalidMessageError
    case noResponseExpectedError

    public func descriptionString() -> String {
        switch self {
        case .transportLayerError: return "Failed to send data via the given Transport Layer"
        case .receivedInvalidMessageError: return "Data received was not a valid CoAP Message"
        case .noResponseExpectedError: return "The recipient does not respond"
        }
    }
}

// MARK: - SCServer

public final class SCServer: NSObject, @unchecked Sendable {
    private final class SCAddressWrapper: NSObject {
        let hostname: String
        let port: UInt16

        override var hash: Int { hostname.hashValue &+ port.hashValue }

        init(hostname: String, port: UInt16) {
            self.hostname = hostname
            self.port = port
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? SCAddressWrapper else { return false }
            return other.hostname == hostname && other.port == port
        }
    }

    // MARK: Public properties

    public weak var delegate: SCServerDelegate?
    public var autoBlock2SZX: UInt? = 2 {
        didSet { if let newValue = autoBlock2SZX { autoBlock2SZX = min(6, newValue) } }
    }
    public var autoWellKnownCore = true
    public lazy var resources: [SCResourceModel] = []

    // MARK: Private properties

    private var transportLayerObject: SCCoAPTransportLayerProtocol
    private lazy var pendingMessagesForEndpoints = [SCAddressWrapper: [(SCMessage, Timer?)]]()
    private lazy var registeredObserverForResource = [SCResourceModel: [(UInt64, String, UInt16, UInt, UInt?)]]()
    private lazy var block1UploadsForEndpoints = [SCAddressWrapper: [(SCResourceModel, UInt, Data?)]]()

    // MARK: Initialization

    public init?(
        delegate: SCServerDelegate?,
        transportLayerObject: SCCoAPTransportLayerProtocol = SCCoAPUDPTransport(port: 5683)
    ) {
        self.delegate = delegate
        self.transportLayerObject = transportLayerObject
        super.init()
        do {
            try start()
            self.transportLayerObject.transportLayerDelegate = self
        } catch {
            return nil
        }
    }

    public func start() throws {
        try transportLayerObject.startListening()
    }

    public func close() {
        transportLayerObject.closeTransmission()
    }

    public func reset() {
        pendingMessagesForEndpoints = [:]
        registeredObserverForResource = [:]
        block1UploadsForEndpoints = [:]
        resources = []
    }

    public func didCompleteAsynchronousRequestForOriginalMessage(
        _ message: SCMessage,
        resource: SCResourceModel,
        values: (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?, locationUri: String?)
    ) {
        let type: SCType = message.type == .confirmable ? .confirmable : .nonConfirmable
        if let separateMessage = createMessageForValues(
            values,
            withType: type,
            relatedMessage: message,
            requestedResource: resource
        ) {
            separateMessage.messageId = UInt16(UInt32.random(in: 1 ... 0xFFFF))
            setupReliableTransmissionOfMessage(separateMessage, forResource: resource)
        }
    }

    public func updateRegisteredObserversForResource(_ resource: SCResourceModel) {
        if var valueArray = registeredObserverForResource[resource] {
            for i in 0 ..< valueArray.count {
                let (token, hostname, port, sequenceNumber, preferredBlock2SZX) = valueArray[i]
                let notification = SCMessage(
                    code: SCCodeValue(classValue: 2, detailValue: 5)!,
                    type: .confirmable,
                    payload: resource.dataRepresentation
                )
                notification.token = token
                notification.messageId = UInt16(UInt32.random(in: 1 ... 0xFFFF))
                notification.hostName = hostname
                notification.port = port
                let newSequenceNumber = (sequenceNumber + 1) % UInt(pow(2.0, 24))
                var byteArray = newSequenceNumber.toByteArray()
                notification.addOption(
                    SCOption.observe.rawValue,
                    data: Data(bytes: &byteArray, count: byteArray.count)
                )
                handleBlock2ServerRequirementsForMessage(notification, preferredBlockSZX: preferredBlock2SZX)
                valueArray[i] = (token, hostname, port, newSequenceNumber, preferredBlock2SZX)
                registeredObserverForResource[resource] = valueArray
                setupReliableTransmissionOfMessage(notification, forResource: resource)
            }
        }
        delegate?.swiftCoapServer(self, willUpdatedObserversForResource: resource)
    }

    // MARK: Private

    private func setupReliableTransmissionOfMessage(
        _ message: SCMessage,
        forResource resource: SCResourceModel
    ) {
        guard let host = message.hostName, let port = message.port else { return }
        var timer: Timer?
        if message.type == .confirmable {
            message.resourceForConfirmableResponse = resource
            let timeout = SCMessage.kAckTimeout * 2.0
                * (SCMessage.kAckRandomFactor
                    - Double.random(in: 0 ..< 1).truncatingRemainder(dividingBy: 0.5))
            let newTimer = Timer(
                timeInterval: timeout,
                target: self,
                selector: #selector(SCServer.handleRetransmission(_:)),
                userInfo: [
                    "retransmissionCount": 1,
                    "totalTime": timeout,
                    "message": message,
                    "resource": resource
                ],
                repeats: false
            )
            timer = newTimer
            RunLoop.main.add(newTimer, forMode: .common)
        }
        sendMessage(message)
        let addressWrapper = SCAddressWrapper(hostname: host, port: port)
        if var contextArray = pendingMessagesForEndpoints[addressWrapper] {
            contextArray += [(message, timer)]
            pendingMessagesForEndpoints[addressWrapper] = contextArray
        } else {
            pendingMessagesForEndpoints[addressWrapper] = [(message, timer)]
        }
    }

    private func sendMessageWithType(
        _ type: SCType,
        code: SCCodeValue,
        payload: Data?,
        messageId: UInt16,
        hostname: String,
        port: UInt16,
        token: UInt64 = 0,
        options: [Int: [Data]]? = nil
    ) {
        let emptyMessage = SCMessage(code: code, type: type, payload: payload)
        emptyMessage.messageId = messageId
        emptyMessage.token = token
        emptyMessage.hostName = hostname
        emptyMessage.port = port
        if let opt = options {
            emptyMessage.options = opt
        }
        sendMessage(emptyMessage)
    }

    private func sendMessage(_ message: SCMessage) {
        guard let data = message.toData(), let host = message.hostName, let port = message.port else {
            return
        }
        do {
            try transportLayerObject.sendCoAPData(data, toHost: host, port: port)
        } catch SCCoAPTransportLayerError.sendError(let errorDescription) {
            notifyDelegateWithTransportLayerErrorDescription(errorDescription)
        } catch SCCoAPTransportLayerError.setupError(let errorDescription) {
            notifyDelegateWithTransportLayerErrorDescription(errorDescription)
        } catch {
            notifyDelegateWithTransportLayerErrorDescription(error.localizedDescription)
        }
    }

    @objc private func handleRetransmission(_ timer: Timer) {
        guard let userInfoDict = timer.userInfo as? [String: Any],
              let retransmissionCount = userInfoDict["retransmissionCount"] as? Int,
              let totalTime = userInfoDict["totalTime"] as? Double,
              let message = userInfoDict["message"] as? SCMessage,
              let resource = userInfoDict["resource"] as? SCResourceModel else { return }

        sendMessage(message)
        delegate?.swiftCoapServer(self, didSendSeparateResponseMessage: message, number: retransmissionCount)

        guard let hostname = message.hostName, let port = message.port else { return }
        let wrapper = SCAddressWrapper(hostname: hostname, port: port)
        guard var contextArray = pendingMessagesForEndpoints[wrapper] else { return }

        let nextTimer: Timer
        if retransmissionCount < SCMessage.kMaxRetransmit {
            let timeout = SCMessage.kAckTimeout
                * pow(2.0, Double(retransmissionCount))
                * (SCMessage.kAckRandomFactor
                    - Double.random(in: 0 ..< 1).truncatingRemainder(dividingBy: 0.5))
            nextTimer = Timer(
                timeInterval: timeout,
                target: self,
                selector: #selector(SCServer.handleRetransmission(_:)),
                userInfo: [
                    "retransmissionCount": retransmissionCount + 1,
                    "totalTime": totalTime + timeout,
                    "message": message,
                    "resource": resource
                ],
                repeats: false
            )
        } else {
            nextTimer = Timer(
                timeInterval: SCMessage.kMaxTransmitWait - totalTime,
                target: self,
                selector: #selector(SCServer.notifyNoResponseExpected(_:)),
                userInfo: ["message": message, "resource": resource],
                repeats: false
            )
        }
        RunLoop.main.add(nextTimer, forMode: .common)

        for i in 0 ..< contextArray.count where contextArray[i].0 == message {
            contextArray[i] = (contextArray[i].0, nextTimer)
            pendingMessagesForEndpoints[wrapper] = contextArray
            break
        }
    }

    @objc private func notifyNoResponseExpected(_ timer: Timer) {
        guard let userInfoDict = timer.userInfo as? [String: Any],
              let message = userInfoDict["message"] as? SCMessage,
              let resource = userInfoDict["resource"] as? SCResourceModel else { return }

        removeContextForMessage(message)
        notifyDelegateWithErrorCode(.noResponseExpectedError)

        if message.options[SCOption.observe.rawValue] != nil,
           let hostname = message.hostName,
           let port = message.port {
            deregisterObserveForResource(resource, hostname: hostname, port: port)
        }
    }

    private func notifyDelegateWithTransportLayerErrorDescription(_ errorDescription: String) {
        delegate?.swiftCoapServer(
            self,
            didFailWithError: NSError(
                domain: SCMessage.kCoapErrorDomain,
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: errorDescription]
            )
        )
    }

    private func removeContextForMessage(_ message: SCMessage) {
        guard let hostname = message.hostName, let port = message.port else { return }
        let wrapper = SCAddressWrapper(hostname: hostname, port: port)
        guard var contextArray = pendingMessagesForEndpoints[wrapper] else { return }

        for i in 0 ..< contextArray.count where contextArray[i].0.messageId == message.messageId {
            if let oldTimer = contextArray[i].1 { oldTimer.invalidate() }
            if message.type == .reset,
               contextArray[i].0.options[SCOption.observe.rawValue] != nil,
               let resource = contextArray[i].0.resourceForConfirmableResponse {
                deregisterObserveForResource(resource, hostname: hostname, port: port)
            }
            contextArray.remove(at: i)
            if contextArray.isEmpty {
                pendingMessagesForEndpoints.removeValue(forKey: wrapper)
            } else {
                pendingMessagesForEndpoints[wrapper] = contextArray
            }
            break
        }
    }

    private func notifyDelegateWithErrorCode(_ code: SCServerErrorCode) {
        delegate?.swiftCoapServer(
            self,
            didFailWithError: NSError(
                domain: SCMessage.kCoapErrorDomain,
                code: code.rawValue,
                userInfo: [NSLocalizedDescriptionKey: code.descriptionString()]
            )
        )
    }

    private func handleBlock2ServerRequirementsForMessage(
        _ message: SCMessage,
        preferredBlockSZX: UInt?
    ) {
        var req = autoBlock2SZX
        if let adjustedSZX = preferredBlockSZX {
            if let currentSZX = req {
                req = min(currentSZX, adjustedSZX)
            } else {
                req = adjustedSZX
            }
        }

        if let activeBlock2SZX = req,
           let currentPayload = message.payload,
           currentPayload.count > Int(pow(2, Double(4 + activeBlock2SZX))) {
            let blockValue = UInt(activeBlock2SZX) + 8
            var byteArray = blockValue.toByteArray()
            message.addOption(SCOption.block2.rawValue, data: Data(bytes: &byteArray, count: byteArray.count))
            message.payload = currentPayload.subdata(in: 0 ..< Int(pow(2, Double(activeBlock2SZX + 4))))
        }
    }

    private func createMessageForValues(
        _ values: (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?, locationUri: String?),
        withType type: SCType,
        relatedMessage message: SCMessage,
        requestedResource resource: SCResourceModel
    ) -> SCMessage? {
        let responseMessage = SCMessage(code: values.statusCode, type: type, payload: values.payloadData)

        if let contentFormat = values.contentFormat {
            var contentFormatByteArray = contentFormat.rawValue.toByteArray()
            responseMessage.addOption(
                SCOption.contentFormat.rawValue,
                data: Data(bytes: &contentFormatByteArray, count: contentFormatByteArray.count)
            )
        }

        if let locationUri = values.locationUri,
           let (pathDataArray, queryDataArray) = SCMessage.getPathAndQueryDataArrayFromUriString(locationUri),
           !pathDataArray.isEmpty {
            responseMessage.options[SCOption.locationPath.rawValue] = pathDataArray
            if !queryDataArray.isEmpty {
                responseMessage.options[SCOption.locationQuery.rawValue] = queryDataArray
            }
        }

        if message.code == SCCodeValue(classValue: 0, detailValue: 1)! {
            if let maxAgeVal = resource.maxAgeValue {
                var byteArray = maxAgeVal.toByteArray()
                responseMessage.addOption(
                    SCOption.maxAge.rawValue,
                    data: Data(bytes: &byteArray, count: byteArray.count)
                )
            }
            if let etag = resource.etag {
                responseMessage.addOption(SCOption.etag.rawValue, data: etag)
            }
        }

        // Block 2
        if let block2ValueArray = message.options[SCOption.block2.rawValue],
           let block2Data = block2ValueArray.first {
            var actualValue = UInt.fromData(block2Data)
            var requestedBlockSZX = min(actualValue & 0b111, 6)
            actualValue >>= 4

            if let activeBlock2SZX = autoBlock2SZX, activeBlock2SZX < requestedBlockSZX {
                requestedBlockSZX = activeBlock2SZX
            }

            let fixedByteSize = pow(2, Double(requestedBlockSZX + 4))

            if let currentPayload = values.payloadData {
                let blocksCount = UInt(ceil(Double(currentPayload.count) / fixedByteSize))
                if actualValue >= blocksCount {
                    respondWithErrorCode(
                        SCCodeSample.badOption.codeValue(),
                        diagnosticPayload: "Invalid Block Requested".data(using: .utf8),
                        forMessage: message,
                        withType: message.type == .confirmable ? .acknowledgement : .nonConfirmable
                    )
                    return nil
                }

                var nextBlockLength: Int
                var blockValue = (UInt(actualValue) << 4) + UInt(requestedBlockSZX)
                if actualValue < blocksCount - 1 {
                    blockValue += 8
                    nextBlockLength = Int(fixedByteSize)
                } else {
                    nextBlockLength = currentPayload.count - Int(fixedByteSize) * Int(actualValue)
                }
                var byteArray = blockValue.toByteArray()
                responseMessage.addOption(
                    SCOption.block2.rawValue,
                    data: Data(bytes: &byteArray, count: byteArray.count)
                )
                let startPos = Int(fixedByteSize) * Int(actualValue)
                responseMessage.payload = currentPayload.subdata(in: startPos ..< startPos + nextBlockLength)
            }
        } else {
            handleBlock2ServerRequirementsForMessage(responseMessage, preferredBlockSZX: nil)
        }

        // Block 1 echo
        if let block1ValueArray = message.options[SCOption.block1.rawValue] {
            responseMessage.options[SCOption.block1.rawValue] = block1ValueArray
        }

        // Observe
        if resource.observable,
           let observeValueArray = message.options[SCOption.observe.rawValue],
           let observeValue = observeValueArray.first,
           let hostname = message.hostName,
           let port = message.port {
            if !observeValue.isEmpty, UInt.fromData(observeValue) == 1 {
                deregisterObserveForResource(resource, hostname: hostname, port: port)
            } else {
                var currentSequenceNumber: UInt = 0
                var preferredBlock2SZX: UInt?
                if let block2ValueArray = message.options[SCOption.block2.rawValue],
                   let block2Data = block2ValueArray.first {
                    preferredBlock2SZX = UInt.fromData(block2Data) & 0b111
                }

                var newValueArray: [(UInt64, String, UInt16, UInt, UInt?)]
                if var valueArray = registeredObserverForResource[resource] {
                    if let index = getIndexOfObserverInValueArray(valueArray, hostname: hostname, port: port) {
                        let existing = valueArray[index]
                        let newSequenceNumber = (existing.3 + 1) % UInt(pow(2.0, 24))
                        currentSequenceNumber = newSequenceNumber
                        valueArray[index] = (message.token, hostname, port, newSequenceNumber, preferredBlock2SZX)
                    } else {
                        valueArray.append((message.token, hostname, port, 0, preferredBlock2SZX))
                    }
                    newValueArray = valueArray
                } else {
                    newValueArray = [(message.token, hostname, port, 0, preferredBlock2SZX)]
                }

                registeredObserverForResource[resource] = newValueArray
                var byteArray = currentSequenceNumber.toByteArray()
                responseMessage.addOption(
                    SCOption.observe.rawValue,
                    data: Data(bytes: &byteArray, count: byteArray.count)
                )
            }
        }

        responseMessage.messageId = message.messageId
        responseMessage.token = message.token
        responseMessage.hostName = message.hostName
        responseMessage.port = message.port
        return responseMessage
    }

    private func deregisterObserveForResource(_ resource: SCResourceModel, hostname: String, port: UInt16) {
        guard var valueArray = registeredObserverForResource[resource],
              let index = getIndexOfObserverInValueArray(valueArray, hostname: hostname, port: port) else {
            return
        }
        valueArray.remove(at: index)
        if valueArray.isEmpty {
            registeredObserverForResource.removeValue(forKey: resource)
        } else {
            registeredObserverForResource[resource] = valueArray
        }
    }

    private func getIndexOfObserverInValueArray(
        _ valueArray: [(UInt64, String, UInt16, UInt, UInt?)],
        hostname: String,
        port: UInt16
    ) -> Int? {
        for i in 0 ..< valueArray.count {
            let (_, currentHost, currentPort, _, _) = valueArray[i]
            if currentHost == hostname && currentPort == port { return i }
        }
        return nil
    }

    private func retrievePayloadAfterBlock1HandlingWithMessage(
        _ message: SCMessage,
        resultResource: SCResourceModel
    ) -> Data? {
        var currentPayload = message.payload

        guard let block1ValueArray = message.options[SCOption.block1.rawValue],
              let blockData = block1ValueArray.first,
              let hostname = message.hostName,
              let port = message.port else {
            return currentPayload
        }

        let blockAsInt = UInt.fromData(blockData)
        let blockNumber = blockAsInt >> 4
        let wrapper = SCAddressWrapper(hostname: hostname, port: port)

        if var uploadArray = block1UploadsForEndpoints[wrapper] {
            for i in 0 ..< uploadArray.count {
                let (resource, sequenceNumber, storedPayload) = uploadArray[i]
                guard resource == resultResource else { continue }

                if sequenceNumber + 1 != blockNumber {
                    respondWithErrorCode(
                        SCCodeSample.requestEntityIncomplete.codeValue(),
                        diagnosticPayload: "Incomplete Transmission".data(using: .utf8),
                        forMessage: message,
                        withType: message.type == .confirmable ? .acknowledgement : .nonConfirmable
                    )
                    return nil
                }
                var newPayload = storedPayload ?? Data()
                newPayload.append(message.payload ?? Data())
                currentPayload = newPayload

                if blockAsInt & 8 == 8 {
                    uploadArray[i] = (resource, sequenceNumber + 1, currentPayload)
                    block1UploadsForEndpoints[wrapper] = uploadArray
                    sendMessageWithType(
                        .confirmable,
                        code: SCCodeSample.continue.codeValue(),
                        payload: nil,
                        messageId: message.messageId,
                        hostname: hostname,
                        port: port,
                        token: message.token,
                        options: [SCOption.block1.rawValue: block1ValueArray]
                    )
                    return nil
                }

                uploadArray.remove(at: i)
                if uploadArray.isEmpty {
                    block1UploadsForEndpoints.removeValue(forKey: wrapper)
                } else {
                    block1UploadsForEndpoints[wrapper] = uploadArray
                }
                break
            }
        } else if blockNumber == 0 {
            if blockAsInt & 8 == 8 {
                block1UploadsForEndpoints[wrapper] = [(resultResource, 0, currentPayload)]
                sendMessageWithType(
                    .confirmable,
                    code: SCCodeSample.continue.codeValue(),
                    payload: nil,
                    messageId: message.messageId,
                    hostname: hostname,
                    port: port,
                    token: message.token,
                    options: [SCOption.block1.rawValue: block1ValueArray]
                )
                return nil
            }
        } else {
            respondWithErrorCode(
                SCCodeSample.requestEntityIncomplete.codeValue(),
                diagnosticPayload: "Incomplete Transmission".data(using: .utf8),
                forMessage: message,
                withType: message.type == .confirmable ? .acknowledgement : .nonConfirmable
            )
            return nil
        }

        return currentPayload
    }

    public func respondWithErrorCode(
        _ responseCode: SCCodeValue,
        diagnosticPayload: Data?,
        forMessage message: SCMessage,
        withType type: SCType
    ) {
        guard let hostname = message.hostName, let port = message.port else { return }
        sendMessageWithType(
            type,
            code: responseCode,
            payload: diagnosticPayload,
            messageId: message.messageId,
            hostname: hostname,
            port: port,
            token: message.token
        )
        delegate?.swiftCoapServer(
            self,
            didRejectRequestWithCode: message.code,
            forPath: message.completeUriPath(),
            withResponseCode: responseCode
        )
    }
}

// MARK: - Transport Layer Delegate

extension SCServer: SCCoAPTransportLayerDelegate {
    public func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didReceiveData data: Data,
        fromHost host: String,
        port: UInt16
    ) {
        guard let message = SCMessage.fromData(data) else { return }
        message.hostName = host
        message.port = port

        var resultType: SCType
        switch message.type {
        case .confirmable:
            resultType = .acknowledgement
        case .nonConfirmable:
            resultType = .nonConfirmable
        default:
            removeContextForMessage(message)
            return
        }

        if message.code == SCCodeValue(classValue: 0, detailValue: 0)! || message.code.classValue >= 1 {
            if message.type == .confirmable || message.type == .nonConfirmable {
                sendMessageWithType(
                    .reset,
                    code: SCCodeValue(classValue: 0, detailValue: 0)!,
                    payload: nil,
                    messageId: message.messageId,
                    hostname: host,
                    port: port
                )
            }
            return
        }

        let completeUri = message.completeUriPath()

        if completeUri == ".well-known/core", autoWellKnownCore {
            var wellKnownString = ""
            for resource in resources {
                wellKnownString += "</\(resource.name)>"
                if resource != resources.last, !resources.isEmpty {
                    wellKnownString += ","
                }
            }
            if let wellKnownData = wellKnownString.data(using: .utf8) {
                let wellKnownResponseMessage = SCMessage(
                    code: SCCodeValue(classValue: 2, detailValue: 5)!,
                    type: resultType,
                    payload: wellKnownData
                )
                wellKnownResponseMessage.messageId = message.messageId
                wellKnownResponseMessage.token = message.token
                wellKnownResponseMessage.hostName = host
                wellKnownResponseMessage.port = port
                var hashInt = data.hashValue
                wellKnownResponseMessage.addOption(
                    SCOption.etag.rawValue,
                    data: Data(bytes: &hashInt, count: MemoryLayout<Int>.size)
                )
                var contentValue = UInt8(SCContentFormat.linkFormat.rawValue)
                wellKnownResponseMessage.addOption(
                    SCOption.contentFormat.rawValue,
                    data: Data(bytes: &contentValue, count: 1)
                )
                handleBlock2ServerRequirementsForMessage(wellKnownResponseMessage, preferredBlockSZX: nil)
                sendMessage(wellKnownResponseMessage)
                return
            }
        }

        var resultResource: SCResourceModel?
        for resource in resources where resource.name == completeUri {
            resultResource = resource
            break
        }

        guard let resultResource = resultResource else {
            respondWithErrorCode(
                SCCodeValue(classValue: 4, detailValue: 4)!,
                diagnosticPayload: "Not Found".data(using: .utf8),
                forMessage: message,
                withType: resultType
            )
            return
        }

        func didHandleAsyncRequestForRoute(_ route: SCAllowedRoute) -> Bool {
            if resultResource.willHandleDataAsynchronouslyForRoute(
                route,
                queryDictionary: message.uriQueryDictionary(),
                options: message.options,
                originalMessage: message
            ) {
                if message.type == .confirmable {
                    sendMessageWithType(
                        .acknowledgement,
                        code: SCCodeValue(classValue: 0, detailValue: 0)!,
                        payload: nil,
                        messageId: message.messageId,
                        hostname: host,
                        port: port
                    )
                }
                delegate?.swiftCoapServer(
                    self,
                    didHandleRequestWithCode: message.code,
                    forResource: resultResource,
                    withResponseCode: SCCodeValue(classValue: 0, detailValue: 0)!
                )
                return true
            }
            return false
        }

        var resultTuple: (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?, locationUri: String?)?

        switch message.code {
        case SCCodeValue(classValue: 0, detailValue: 1)!
            where resultResource.allowedRoutes & SCAllowedRoute.get.rawValue == SCAllowedRoute.get.rawValue:
            if let existingEtag = resultResource.etag, let etagValueArray = message.options[SCOption.etag.rawValue] {
                for etagData in etagValueArray where etagData == existingEtag {
                    sendMessageWithType(
                        resultType,
                        code: SCCodeSample.valid.codeValue(),
                        payload: nil,
                        messageId: message.messageId,
                        hostname: host,
                        port: port,
                        token: message.token,
                        options: [SCOption.etag.rawValue: [etagData]]
                    )
                    delegate?.swiftCoapServer(
                        self,
                        didHandleRequestWithCode: message.code,
                        forResource: resultResource,
                        withResponseCode: SCCodeSample.valid.codeValue()
                    )
                    return
                }
            }

            if didHandleAsyncRequestForRoute(.get) { return }
            if let (statusCode, payloadData, contentFormat) = resultResource.dataForGet(
                queryDictionary: message.uriQueryDictionary(),
                options: message.options
            ) {
                resultTuple = (statusCode, payloadData, contentFormat, nil)
            }
        case SCCodeValue(classValue: 0, detailValue: 2)!
            where resultResource.allowedRoutes & SCAllowedRoute.post.rawValue == SCAllowedRoute.post.rawValue:
            if let payload = retrievePayloadAfterBlock1HandlingWithMessage(message, resultResource: resultResource) {
                if didHandleAsyncRequestForRoute(.post) { return }
                if let tuple = resultResource.dataForPost(
                    queryDictionary: message.uriQueryDictionary(),
                    options: message.options,
                    requestData: payload
                ) {
                    resultTuple = tuple
                }
            } else {
                return
            }
        case SCCodeValue(classValue: 0, detailValue: 3)!
            where resultResource.allowedRoutes & SCAllowedRoute.put.rawValue == SCAllowedRoute.put.rawValue:
            if let payload = retrievePayloadAfterBlock1HandlingWithMessage(message, resultResource: resultResource) {
                if didHandleAsyncRequestForRoute(.put) { return }
                if let tuple = resultResource.dataForPut(
                    queryDictionary: message.uriQueryDictionary(),
                    options: message.options,
                    requestData: payload
                ) {
                    resultTuple = tuple
                }
            } else {
                return
            }
        case SCCodeValue(classValue: 0, detailValue: 4)!
            where resultResource.allowedRoutes & SCAllowedRoute.delete.rawValue == SCAllowedRoute.delete.rawValue:
            if didHandleAsyncRequestForRoute(.delete) { return }
            if let (statusCode, payloadData, contentFormat) = resultResource.dataForDelete(
                queryDictionary: message.uriQueryDictionary(),
                options: message.options
            ) {
                resultTuple = (statusCode, payloadData, contentFormat, nil)
            }
        default:
            respondWithErrorCode(
                SCCodeSample.methodNotAllowed.codeValue(),
                diagnosticPayload: "Method Not Allowed".data(using: .utf8),
                forMessage: message,
                withType: resultType
            )
            return
        }

        if let finalTuple = resultTuple,
           let responseMessage = createMessageForValues(
            finalTuple,
            withType: resultType,
            relatedMessage: message,
            requestedResource: resultResource
           ) {
            sendMessage(responseMessage)
            delegate?.swiftCoapServer(
                self,
                didHandleRequestWithCode: message.code,
                forResource: resultResource,
                withResponseCode: responseMessage.code
            )
        } else {
            respondWithErrorCode(
                SCCodeSample.methodNotAllowed.codeValue(),
                diagnosticPayload: "Method Not Allowed".data(using: .utf8),
                forMessage: message,
                withType: resultType
            )
        }
    }

    public func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didFailWithError error: NSError
    ) {
        notifyDelegateWithErrorCode(.transportLayerError)
    }
}
