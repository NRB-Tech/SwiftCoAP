//
//  DTLSTransport.swift
//  SwiftCoAP
//

import Foundation
import Network

/// DTLS credential configuration passed to `SCCoAPDTLSTransport`.
///
/// `SecIdentity` is a CoreFoundation class that is not declared `Sendable`, but the
/// enclosing enum is created from a single-owner context and then handed off to the
/// transport, so we mark the payload `@unchecked Sendable` for bridging purposes.
public enum SCDTLSCredentials: @unchecked Sendable {
    /// Pre-shared key mode. See RFC 7925 §4 / RFC 4279.
    /// - Parameters:
    ///   - identity: PSK identity (sent as a hint to the server).
    ///   - key: Pre-shared key material.
    case psk(identity: Data, key: Data)

    /// Certificate mode backed by a `SecIdentity`. The transport will not perform
    /// additional chain validation beyond the system default unless you pass a
    /// `trustEvaluator` to the transport initializer.
    case certificate(SecIdentity)

    /// No DTLS (useful for debugging). NOT permitted by RFC 7252 for `coaps`.
    case none
}

/// DTLS-over-UDP CoAP transport built on `NWConnection`. Used for `coaps://` endpoints.
///
/// The transport creates a fresh `NWConnection` the first time `sendCoAPData` is called;
/// subsequent sends reuse the same connection. On failure or `closeTransmission()` it tears
/// the connection down.
public final class SCCoAPDTLSTransport: NSObject, @unchecked Sendable {
    public weak var transportLayerDelegate: SCCoAPTransportLayerDelegate?

    private let credentials: SCDTLSCredentials
    private let trustEvaluator: (@Sendable (sec_trust_t) -> Bool)?
    private let queue = DispatchQueue(label: "io.nrbtech.SwiftCoAP.dtls")

    private var connection: NWConnection?
    private var remoteHost: String?
    private var remotePort: UInt16?

    // MARK: Init

    /// - Parameters:
    ///   - credentials: PSK or certificate material.
    ///   - trustEvaluator: Optional handler for server trust verification. Return `true` to
    ///     accept the connection. If `nil`, the default system trust evaluation is used.
    public init(
        credentials: SCDTLSCredentials,
        trustEvaluator: (@Sendable (sec_trust_t) -> Bool)? = nil
    ) {
        self.credentials = credentials
        self.trustEvaluator = trustEvaluator
        super.init()
    }

    // MARK: Private

    private func makeParameters() -> NWParameters {
        let dtlsOptions = NWProtocolTLS.Options()
        let udpOptions = NWProtocolUDP.Options()

        switch credentials {
        case .psk(let identity, let key):
            let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
            let identityData = identity.withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(
                dtlsOptions.securityProtocolOptions,
                keyData as __DispatchData,
                identityData as __DispatchData
            )
            // Require a PSK-capable cipher suite. RFC 7925 mandates TLS_PSK_WITH_AES_128_CCM_8
            // (0xC0A8) as the minimum-to-implement cipher suite for constrained devices.
            if let ccm8 = tls_ciphersuite_t(rawValue: 0xC0A8) {
                sec_protocol_options_append_tls_ciphersuite(
                    dtlsOptions.securityProtocolOptions,
                    ccm8
                )
            }
        case .certificate(let identity):
            guard let secIdentity = sec_identity_create(identity) else {
                break
            }
            sec_protocol_options_set_local_identity(
                dtlsOptions.securityProtocolOptions,
                secIdentity
            )
        case .none:
            break
        }

        if let trustEvaluator = trustEvaluator {
            sec_protocol_options_set_verify_block(
                dtlsOptions.securityProtocolOptions,
                { _, trust, completion in
                    completion(trustEvaluator(trust))
                },
                queue
            )
        }

        return NWParameters(dtls: dtlsOptions, udp: udpOptions)
    }

    private func ensureConnection(host: String, port: UInt16) throws {
        if let existing = connection,
           remoteHost == host,
           remotePort == port,
           existing.state != .cancelled {
            return
        }

        connection?.cancel()

        let parameters = makeParameters()
        let endpoint = NWEndpoint.hostPort(
            host: .init(host),
            port: .init(integerLiteral: UInt16(port))
        )
        let newConnection = NWConnection(to: endpoint, using: parameters)

        newConnection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            if case .failed(let error) = state {
                let nsError = error as NSError
                self.transportLayerDelegate?.transportLayerObject(self, didFailWithError: nsError)
            }
        }

        connection = newConnection
        remoteHost = host
        remotePort = port

        newConnection.start(queue: queue)
        receiveNext(on: newConnection)
    }

    private func receiveNext(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self = self else { return }

            if let data = data, !data.isEmpty, let host = self.remoteHost, let port = self.remotePort {
                self.transportLayerDelegate?.transportLayerObject(
                    self,
                    didReceiveData: data,
                    fromHost: host,
                    port: port
                )
            }

            if let error = error {
                let nsError = error as NSError
                self.transportLayerDelegate?.transportLayerObject(self, didFailWithError: nsError)
                return
            }

            if connection.state != .cancelled {
                self.receiveNext(on: connection)
            }
        }
    }
}

extension SCCoAPDTLSTransport: SCCoAPTransportLayerProtocol {
    public func sendCoAPData(_ data: Data, toHost host: String, port: UInt16) throws {
        try ensureConnection(host: host, port: port)

        guard let connection = connection else {
            throw SCCoAPTransportLayerError.setupError(
                errorDescription: "DTLS connection unavailable"
            )
        }

        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self = self, let error = error else { return }
            let nsError = error as NSError
            self.transportLayerDelegate?.transportLayerObject(self, didFailWithError: nsError)
        })
    }

    public func closeTransmission() {
        connection?.cancel()
        connection = nil
        remoteHost = nil
        remotePort = nil
    }

    public func startListening() throws {
        // No-op: DTLS is a connected transport; `sendCoAPData` establishes the flow on demand.
    }
}
