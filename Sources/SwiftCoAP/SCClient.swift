//
//  SCClient.swift
//  SwiftCoAP
//
//  Created by Wojtek Kordylewski on 03.05.15.
//  Copyright (c) 2015 Wojtek Kordylewski. All rights reserved.
//

import Foundation

// MARK: - SCClientDelegate

@objc public protocol SCClientDelegate {
    /// The client received a valid CoAP response.
    func swiftCoapClient(_ client: SCClient, didReceiveMessage message: SCMessage)

    /// An error occurred during or before transmission (see `SCClientErrorCode`).
    @objc optional func swiftCoapClient(_ client: SCClient, didFailWithError error: NSError)

    /// Invoked after a successful send. `number` is the 1-based attempt counter for retransmissions.
    @objc optional func swiftCoapClient(_ client: SCClient, didSendMessage message: SCMessage, number: Int)
}

// MARK: - SCClientErrorCode

public enum SCClientErrorCode: Int, Sendable {
    case transportLayerSendError
    case messageInvalidForSendingError
    case receivedInvalidMessageError
    case noResponseExpectedError
    case proxyingError

    public func descriptionString() -> String {
        switch self {
        case .transportLayerSendError: return "Failed to send data via the given Transport Layer"
        case .messageInvalidForSendingError: return "CoAP-Message is not valid"
        case .receivedInvalidMessageError: return "Data received was not a valid CoAP Message"
        case .noResponseExpectedError: return "The recipient does not respond"
        case .proxyingError: return "HTTP-URL Request could not be sent"
        }
    }
}

// MARK: - SCClient

public final class SCClient: NSObject, @unchecked Sendable {
    // MARK: Constants

    public let kMaxObserveOptionValue: UInt = 8_388_608

    // MARK: Public properties

    public weak var delegate: SCClientDelegate?

    /// If `true`, a random token of 4-8 bytes is attached to outgoing messages.
    public var sendToken = true

    /// If non-nil, Block1 transfer will be used automatically when the payload size exceeds
    /// `2^(autoBlock1SZX + 4)`. Valid values are 0-6.
    public var autoBlock1SZX: UInt? = 2 {
        didSet { if let newValue = autoBlock1SZX { autoBlock1SZX = min(6, newValue) } }
    }

    /// If non-nil, all messages will be sent via HTTP to the given proxy address.
    public var httpProxyingData: (hostName: String, port: UInt16)?
    public var cachingActive = false
    public var disableRetransmissions = false

    public private(set) var isMessageInTransmission = false

    // MARK: Private properties

    private var transportLayerObject: SCCoAPTransportLayerProtocol
    private var transmissionTimer: Timer?
    private var messageInTransmission: SCMessage?
    private var currentMessageId: UInt16 = UInt16(UInt32.random(in: 1 ... 0xFFFF))
    private var retransmissionCounter = 0
    private var currentTransmitWait = 0.0
    private var recentNotificationInfo: (Date, UInt)?
    private lazy var cachedMessagePairs = [SCMessage: SCMessage]()

    // MARK: Initialization

    public init(
        delegate: SCClientDelegate? = nil,
        transportLayerObject: SCCoAPTransportLayerProtocol = SCCoAPUDPTransport()
    ) {
        self.delegate = delegate
        self.transportLayerObject = transportLayerObject
        super.init()
        self.transportLayerObject.transportLayerDelegate = self
    }

    /// Replace the underlying transport (e.g. swap UDP for DTLS). Safe to call between transmissions.
    public func setTransport(_ transport: SCCoAPTransportLayerProtocol) {
        transportLayerObject.closeTransmission()
        transport.transportLayerDelegate = self
        transportLayerObject = transport
    }

    // MARK: Public API

    public func sendCoAPMessage(_ message: SCMessage, hostName: String, port: UInt16) {
        currentMessageId = (currentMessageId % 0xFFFF) + 1

        message.hostName = hostName
        message.port = port
        message.messageId = currentMessageId
        message.timeStamp = Date()

        messageInTransmission = message

        if sendToken {
            let high = UInt64(UInt32.random(in: 1 ... .max))
            let low = UInt64(UInt32.random(in: 1 ... .max))
            message.token = low + (high << 32)
        }

        if cachingActive, message.code == SCCodeValue(classValue: 0, detailValue: 1)! {
            for cachedMessage in cachedMessagePairs.keys
            where cachedMessage.equalForCachingWithMessage(message) {
                if cachedMessage.isFresh() {
                    if message.options[SCOption.observe.rawValue] == nil {
                        cachedMessage.options[SCOption.observe.rawValue] = nil
                    }
                    if let cached = cachedMessagePairs[cachedMessage] {
                        delegate?.swiftCoapClient(self, didReceiveMessage: cached)
                        handleBlock2WithMessage(cached)
                    }
                    return
                } else {
                    cachedMessagePairs[cachedMessage] = nil
                    break
                }
            }
        }

        if httpProxyingData != nil {
            sendHttpMessageFromCoAPMessage(message)
            return
        }

        if message.blockBody == nil, let autoB1SZX = autoBlock1SZX, let payload = message.payload {
            let fixedByteSize = pow(2, Double(autoB1SZX) + 4)
            let blocksCount = ceil(Double(payload.count) / fixedByteSize)
            if blocksCount > 1 {
                message.blockBody = payload
                let blockValue = 8 + UInt(autoB1SZX)
                sendBlock1MessageForCurrentContext(
                    payload: payload.subdata(in: 0 ..< Int(fixedByteSize)),
                    blockValue: blockValue
                )
                return
            }
        }

        initiateSending()
    }

    /// Cancel an active observation by resending the original message with an `Observe` value of 1.
    public func cancelObserve() {
        guard let current = messageInTransmission else { return }
        let cancelMessage = SCMessage(
            code: SCCodeValue(classValue: 0, detailValue: 1)!,
            type: .nonConfirmable,
            payload: nil
        )
        cancelMessage.token = current.token
        cancelMessage.options = current.options
        currentMessageId = (currentMessageId % 0xFFFF) + 1
        cancelMessage.messageId = currentMessageId
        cancelMessage.hostName = current.hostName
        cancelMessage.port = current.port
        cancelMessage.options[SCOption.observe.rawValue] = [Data([0x01])]
        if let messageData = cancelMessage.toData(),
           let host = current.hostName,
           let port = current.port {
            sendCoAPMessageOverTransportLayerWithData(messageData, host: host, port: port)
        }
    }

    /// Tear down the transport and cancel any active timers. Call this when you no longer expect a response.
    public func closeTransmission() {
        transportLayerObject.closeTransmission()
        messageInTransmission = nil
        isMessageInTransmission = false
        transmissionTimer?.invalidate()
        transmissionTimer = nil
        recentNotificationInfo = nil
        cachedMessagePairs = [:]
    }

    // MARK: Private

    private func initiateSending() {
        isMessageInTransmission = true
        transmissionTimer?.invalidate()
        transmissionTimer = nil
        recentNotificationInfo = nil

        if messageInTransmission?.type == .confirmable, !disableRetransmissions {
            retransmissionCounter = 0
            currentTransmitWait = 0
            sendWithRetransmissionHandling()
        } else {
            sendPendingMessage()
        }
    }

    @objc private func sendWithRetransmissionHandling() {
        sendPendingMessage()

        if retransmissionCounter < SCMessage.kMaxRetransmit {
            let timeout = SCMessage.kAckTimeout
                * pow(2.0, Double(retransmissionCounter))
                * (SCMessage.kAckRandomFactor
                    - (Double.random(in: 0 ..< 1).truncatingRemainder(dividingBy: 0.5)))
            currentTransmitWait += timeout
            let timer = Timer(
                timeInterval: timeout,
                target: self,
                selector: #selector(SCClient.sendWithRetransmissionHandling),
                userInfo: nil,
                repeats: false
            )
            transmissionTimer = timer
            retransmissionCounter += 1
            RunLoop.main.add(timer, forMode: .common)
        } else {
            let timer = Timer(
                timeInterval: SCMessage.kMaxTransmitWait - currentTransmitWait,
                target: self,
                selector: #selector(SCClient.notifyNoResponseExpected),
                userInfo: nil,
                repeats: false
            )
            transmissionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    @objc private func notifyNoResponseExpected() {
        closeTransmission()
        notifyDelegateWithErrorCode(.noResponseExpectedError)
    }

    private func sendPendingMessage() {
        guard let current = messageInTransmission else { return }
        if let data = current.toData(), let host = current.hostName, let port = current.port {
            sendCoAPMessageOverTransportLayerWithData(
                data,
                host: host,
                port: port,
                notifyDelegateAfterSuccess: true
            )
        } else {
            closeTransmission()
            notifyDelegateWithErrorCode(.messageInvalidForSendingError)
        }
    }

    private func sendEmptyMessageWithType(
        _ type: SCType,
        messageId: UInt16,
        toHost host: String,
        port: UInt16
    ) {
        let emptyMessage = SCMessage()
        emptyMessage.type = type
        emptyMessage.messageId = messageId
        if let messageData = emptyMessage.toData() {
            sendCoAPMessageOverTransportLayerWithData(messageData, host: host, port: port)
        }
    }

    private func sendCoAPMessageOverTransportLayerWithData(
        _ data: Data,
        host: String,
        port: UInt16,
        notifyDelegateAfterSuccess: Bool = false
    ) {
        do {
            try transportLayerObject.sendCoAPData(data, toHost: host, port: port)
            if notifyDelegateAfterSuccess, let current = messageInTransmission {
                delegate?.swiftCoapClient?(self, didSendMessage: current, number: retransmissionCounter + 1)
            }
        } catch SCCoAPTransportLayerError.sendError(let errorDescription) {
            notifyDelegateWithTransportLayerErrorDescription(errorDescription)
        } catch SCCoAPTransportLayerError.setupError(let errorDescription) {
            notifyDelegateWithTransportLayerErrorDescription(errorDescription)
        } catch {
            notifyDelegateWithTransportLayerErrorDescription(error.localizedDescription)
        }
    }

    private func notifyDelegateWithTransportLayerErrorDescription(_ errorDescription: String) {
        delegate?.swiftCoapClient?(
            self,
            didFailWithError: NSError(
                domain: SCMessage.kCoapErrorDomain,
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: errorDescription]
            )
        )
    }

    private func notifyDelegateWithErrorCode(_ clientErrorCode: SCClientErrorCode) {
        delegate?.swiftCoapClient?(
            self,
            didFailWithError: NSError(
                domain: SCMessage.kCoapErrorDomain,
                code: clientErrorCode.rawValue,
                userInfo: [NSLocalizedDescriptionKey: clientErrorCode.descriptionString()]
            )
        )
    }

    private func handleBlock2WithMessage(_ message: SCMessage) {
        guard let current = messageInTransmission,
              let block2opt = message.options[SCOption.block2.rawValue],
              let blockData = block2opt.first else { return }
        let actualValue = UInt.fromData(blockData)
        if actualValue & 8 == 8 {
            let blockMessage = SCMessage(code: current.code, type: current.type, payload: current.payload)
            blockMessage.options = current.options
            let newValue = (actualValue & ~8) + 16
            var byteArray = newValue.toByteArray()
            blockMessage.options[SCOption.block2.rawValue] = [Data(bytes: &byteArray, count: byteArray.count)]
            if let host = current.hostName, let port = current.port {
                sendCoAPMessage(blockMessage, hostName: host, port: port)
            }
        } else {
            isMessageInTransmission = false
        }
    }

    private func continueBlock1ForBlockNumber(_ block: Int, szx: UInt) {
        guard let current = messageInTransmission, let blockBody = current.blockBody else { return }
        let byteSize = pow(2, Double(szx) + 4)
        let blocksCount = ceil(Double(blockBody.count) / byteSize)
        guard block < Int(blocksCount) else { return }

        var nextBlockLength: Int
        var blockValue: UInt = (UInt(block) << 4) + UInt(szx)

        if block < Int(blocksCount - 1) {
            nextBlockLength = Int(byteSize)
            blockValue += 8
        } else {
            nextBlockLength = blockBody.count - Int(byteSize) * block
        }

        let startPos = Int(byteSize) * block
        sendBlock1MessageForCurrentContext(
            payload: blockBody.subdata(in: startPos ..< startPos + nextBlockLength),
            blockValue: blockValue
        )
    }

    private func sendBlock1MessageForCurrentContext(payload: Data, blockValue: UInt) {
        guard let current = messageInTransmission else { return }
        let blockMessage = SCMessage(code: current.code, type: current.type, payload: payload)
        blockMessage.options = current.options
        blockMessage.blockBody = current.blockBody
        var byteArray = blockValue.toByteArray()
        blockMessage.options[SCOption.block1.rawValue] = [Data(bytes: &byteArray, count: byteArray.count)]

        if let host = current.hostName, let port = current.port {
            sendCoAPMessage(blockMessage, hostName: host, port: port)
        }
    }

    private func sendHttpMessageFromCoAPMessage(_ message: SCMessage) {
        guard let proxy = httpProxyingData,
              let host = message.hostName,
              let port = message.port else { return }

        var urlRequest = message.toHttpUrlRequest()
        let urlString = "http://\(proxy.hostName):\(proxy.port)/\(host):\(port)"
        urlRequest.url = URL(string: urlString)
        urlRequest.timeoutInterval = SCMessage.kMaxTransmitWait
        urlRequest.cachePolicy = .useProtocolCachePolicy

        URLSession.shared.dataTask(with: urlRequest) { [weak self] data, response, error in
            guard let self = self else { return }
            if error != nil {
                self.notifyDelegateWithErrorCode(.proxyingError)
                return
            }
            guard let httpResponse = response as? HTTPURLResponse else {
                self.notifyDelegateWithErrorCode(.proxyingError)
                return
            }

            let coapResponse = SCMessage.fromHttpUrlResponse(httpResponse, data: data)
            coapResponse.timeStamp = Date()

            if self.cachingActive,
               let current = self.messageInTransmission,
               current.code == SCCodeValue(classValue: 0, detailValue: 1)! {
                self.cachedMessagePairs[current] = SCMessage.copyFromMessage(coapResponse)
            }

            self.delegate?.swiftCoapClient(self, didReceiveMessage: coapResponse)
            self.handleBlock2WithMessage(coapResponse)
        }
        .resume()
    }
}

// MARK: - Transport Layer Delegate

extension SCClient: SCCoAPTransportLayerDelegate {
    public func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didReceiveData data: Data,
        fromHost host: String,
        port: UInt16
    ) {
        guard let message = SCMessage.fromData(data) else {
            notifyDelegateWithErrorCode(.receivedInvalidMessageError)
            return
        }

        guard let current = messageInTransmission else { return }

        // Drop unrelated traffic.
        if message.messageId != current.messageId, message.token != current.token {
            if message.type.rawValue <= SCType.nonConfirmable.rawValue {
                sendEmptyMessageWithType(.reset, messageId: message.messageId, toHost: host, port: port)
            }
            return
        }

        transmissionTimer?.invalidate()
        transmissionTimer = nil

        message.timeStamp = Date()
        message.hostName = host

        if cachingActive, current.code == SCCodeValue(classValue: 0, detailValue: 1)! {
            cachedMessagePairs[current] = SCMessage.copyFromMessage(message)
        }

        // Deduplicate observe notifications (RFC 7641 §3.4).
        if let observeArray = message.options[SCOption.observe.rawValue], let observeValue = observeArray.first {
            let currentNumber = UInt.fromData(observeValue)
            let now = message.timeStamp ?? Date()
            if let info = recentNotificationInfo {
                let (lastDate, lastNumber) = info
                let isNewer = (lastNumber < currentNumber && currentNumber - lastNumber < kMaxObserveOptionValue)
                    || (lastNumber > currentNumber && lastNumber - currentNumber > kMaxObserveOptionValue)
                    || lastDate.compare(now.addingTimeInterval(128)) == .orderedAscending
                guard isNewer else { return }
            }
            recentNotificationInfo = (now, currentNumber)
        }

        delegate?.swiftCoapClient(self, didReceiveMessage: message)

        handleBlock2WithMessage(message)

        if message.code.toCodeSample() == .continue,
           let block1opt = message.options[SCOption.block1.rawValue],
           let blockData = block1opt.first {
            var actualValue = UInt.fromData(blockData)
            let serverSZX = actualValue & 0b111
            actualValue >>= 4
            if serverSZX <= 6, let currentSZX = autoBlock1SZX {
                var blockOffset = 1
                if serverSZX < currentSZX {
                    blockOffset = Int(pow(2, Double(currentSZX - serverSZX)))
                    autoBlock1SZX = serverSZX
                }
                continueBlock1ForBlockNumber(Int(actualValue) + blockOffset, szx: serverSZX)
            }
        }

        if message.type == .confirmable {
            sendEmptyMessageWithType(.acknowledgement, messageId: message.messageId, toHost: host, port: port)
        }

        if (message.type != .acknowledgement || message.code.toCodeSample() != .empty)
            && message.options[SCOption.block2.rawValue] == nil
            && message.code.toCodeSample() != .continue {
            isMessageInTransmission = false
        }
    }

    public func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didFailWithError error: NSError
    ) {
        notifyDelegateWithErrorCode(.transportLayerSendError)
        transmissionTimer?.invalidate()
        transmissionTimer = nil
    }
}
