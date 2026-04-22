//
//  CoAPTransport.swift
//  SwiftCoAP
//

import Foundation

// MARK: - Transport Layer Errors

public enum SCCoAPTransportLayerError: Error, Sendable {
    case setupError(errorDescription: String)
    case sendError(errorDescription: String)
}

// MARK: - Transport Layer Delegate

/// Implemented by `SCClient` / `SCServer` to receive inbound datagrams from a transport.
public protocol SCCoAPTransportLayerDelegate: AnyObject {
    /// Called when the transport receives a datagram that should be parsed as a CoAP message.
    func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didReceiveData data: Data,
        fromHost host: String,
        port: UInt16
    )

    /// Called when the transport encounters an unrecoverable error.
    func transportLayerObject(
        _ transportLayerObject: SCCoAPTransportLayerProtocol,
        didFailWithError error: NSError
    )
}

// MARK: - Transport Layer Protocol

/// Protocol that a concrete CoAP transport (UDP, DTLS, test double) must adopt.
public protocol SCCoAPTransportLayerProtocol: AnyObject {
    /// The `SCClient` or `SCServer` using this transport. Assigned by the caller.
    var transportLayerDelegate: SCCoAPTransportLayerDelegate? { get set }

    /// Send a serialized CoAP datagram to the specified endpoint.
    /// - Throws: `SCCoAPTransportLayerError` when setup or delivery fails.
    func sendCoAPData(_ data: Data, toHost host: String, port: UInt16) throws

    /// Tear down any socket or connection state.
    func closeTransmission()

    /// Prepare the transport to receive inbound datagrams.
    /// Only used by `SCServer`; `SCClient` calls this implicitly on send.
    func startListening() throws
}
