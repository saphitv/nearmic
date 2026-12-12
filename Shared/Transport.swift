import Foundation
import Network
import Security

enum Transport {
    // IANA TLS_PSK_WITH_AES_128_GCM_SHA256, not named in Swift's tls_ciphersuite_t.
    private static let cipher = tls_ciphersuite_t(rawValue: 0x00a8)!
    static let type = "_nearmic._tcp"
    static let queue = DispatchQueue(label: "NearMic.transport", qos: .userInitiated)

    static func parameters(_ key: LinkKey) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let identity = Data("NearMic-v1".utf8)
        sec_protocol_options_add_pre_shared_key(options,
            key.bytes.withUnsafeBytes { DispatchData(bytes: $0) as __DispatchData },
            identity.withUnsafeBytes { DispatchData(bytes: $0) as __DispatchData })
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, cipher)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.serviceClass = .interactiveVoice
        parameters.includePeerToPeer = true
        return parameters
    }

    static func authenticated(_ connection: NWConnection) -> Bool {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return false }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata) == cipher
    }
}

// Each application message in the TLS byte stream starts with a type of known length.
// A status is also the heartbeat when no audio is flowing.
enum Packet: UInt8 {
    case offer = 1, accepted, live, muted, unavailable, audio, computerName, forget, forgotten
    case phone, tablet, standby

    // Advertise support in the last padding byte. Older senders strip control
    // characters, and new senders never send a new packet to an older receiver.
    static func computerInfo(_ name: String) -> Data {
        var bytes = Data(name.utf8.prefix(94))
        while String(data: bytes, encoding: .utf8) == nil { bytes.removeLast() }
        return bytes + Data(count: 95 - bytes.count) + Data([1])
    }

    var needsMicrophone: Bool { self == .live || self == .muted }

    var length: Int {
        switch self {
        case .offer: return 32
        case .computerName: return 96
        case .audio: return 480 * 2
        default: return 0
        }
    }
}

// All channel operations, including callbacks, run on Transport.queue.
final class Channel {
    private let connection: NWConnection
    private var watchdog: DispatchSourceTimer?
    private var lastRead = DispatchTime.now()
    private var pendingAudio = 0
    private var closed = false
    var onReady: () -> Void = {}
    var onPacket: (Packet, Data) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    var status: Packet? {
        didSet { if let status, status != oldValue { send(status) } }
    }

    init(_ connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                guard Transport.authenticated(self.connection) else { self.close(); return }
                self.lastRead = .now()
                self.onReady()
                self.receive(nil)
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: Transport.queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let timeout: UInt64 = self.status == nil ? 10 : 4
            if DispatchTime.now().uptimeNanoseconds - self.lastRead.uptimeNanoseconds > timeout * 1_000_000_000 {
                self.close()
            } else if let status = self.status { self.send(status) }
        }
        watchdog = timer
        timer.resume()
        connection.start(queue: Transport.queue)
    }

    func send(_ packet: Packet, _ data: Data = Data(), completion: (() -> Void)? = nil) {
        guard !closed, data.count == packet.length else { return }
        if packet == .audio {
            guard pendingAudio < 4 else { return }
            pendingAudio += 1
        }
        connection.send(content: Data([packet.rawValue]) + data, completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if packet == .audio { self.pendingAudio -= 1 }
            if error != nil { self.close() } else { completion?() }
        })
    }

    private func receive(_ header: Packet?) {
        guard !closed else { return }
        let size = header?.length ?? 1
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] data, _, _, _ in
            guard let self, !self.closed else { return }
            guard let data, data.count == size, let packet = header ?? Packet(rawValue: data[data.startIndex])
            else { self.close(); return }
            if header == nil, packet.length > 0 { self.receive(packet); return }
            self.lastRead = .now()
            self.onPacket(packet, header == nil ? Data() : data)
            self.receive(nil)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        watchdog?.cancel()
        connection.cancel()
        onClose()
    }
}
