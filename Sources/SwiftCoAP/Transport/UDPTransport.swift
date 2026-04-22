//
//  UDPTransport.swift
//  SwiftCoAP
//

import Foundation
import CocoaAsyncSocket

/// Plain-UDP CoAP transport built on `GCDAsyncUdpSocket`. Used for `coap://` endpoints.
public final class SCCoAPUDPTransport: NSObject, @unchecked Sendable {
    public weak var transportLayerDelegate: SCCoAPTransportLayerDelegate?

    private var udpSocket: GCDAsyncUdpSocket?
    private let port: UInt16
    private var udpSocketTag = 0

    public convenience override init() {
        self.init(port: 0)
    }

    public init(port: UInt16) {
        self.port = port
        super.init()
    }

    private func setUpUdpSocket() throws {
        let socket = GCDAsyncUdpSocket(delegate: self, delegateQueue: DispatchQueue.main)
        try socket.bind(toPort: port)
        try socket.beginReceiving()
        udpSocket = socket
    }
}

extension SCCoAPUDPTransport: SCCoAPTransportLayerProtocol {
    public func sendCoAPData(_ data: Data, toHost host: String, port: UInt16) throws {
        try startListening()
        udpSocket?.send(data, toHost: host, port: port, withTimeout: 0, tag: udpSocketTag)
        udpSocketTag = (udpSocketTag % Int.max) + 1
    }

    public func closeTransmission() {
        udpSocket?.close()
        udpSocket = nil
    }

    public func startListening() throws {
        guard udpSocket == nil else { return }
        do {
            try setUpUdpSocket()
        } catch {
            udpSocket?.close()
            udpSocket = nil
            throw SCCoAPTransportLayerError.setupError(
                errorDescription: "Failed to set up UDP socket: \(error.localizedDescription)"
            )
        }
    }
}

extension SCCoAPUDPTransport: GCDAsyncUdpSocketDelegate {
    public func udpSocket(
        _ sock: GCDAsyncUdpSocket,
        didReceive data: Data,
        fromAddress address: Data,
        withFilterContext filterContext: Any?
    ) {
        let host = GCDAsyncUdpSocket.host(fromAddress: address) ?? ""
        let port = GCDAsyncUdpSocket.port(fromAddress: address)
        transportLayerDelegate?.transportLayerObject(
            self,
            didReceiveData: data,
            fromHost: host,
            port: port
        )
    }

    public func udpSocket(
        _ sock: GCDAsyncUdpSocket,
        didNotSendDataWithTag tag: Int,
        dueToError error: Error?
    ) {
        guard let error = error else { return }
        transportLayerDelegate?.transportLayerObject(self, didFailWithError: error as NSError)
    }
}
